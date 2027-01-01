<p align="center">
  <img src="docs/assets/hermes-angel-cover.jpg" alt="Hermes Angel — Plug-and-Play AI Troubleshooting USB" width="420" />
</p>

<h1 align="center">Hermes Angel</h1>

<p align="center">
  <strong>A standalone, plug-and-play USB computer troubleshooting &amp; Secure Boot rescue toolkit powered by <a href="https://github.com/NousResearch/hermes-agent">Nous Hermes Light</a>.</strong>
</p>

<p align="center">
  <a href="https://github.com/ManaEngineer/hermes-angel/actions/workflows/ci.yml"><img src="https://github.com/ManaEngineer/hermes-angel/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/platforms-Windows%20%7C%20macOS%20%7C%20Linux%20%7C%20UEFI%20Rescue-0ea5e9" alt="Platforms" />
  <img src="https://img.shields.io/badge/vault-AES--256%20%2B%20HMAC--SHA256-22c55e" alt="AES-256 Vault" />
</p>

Hermes Angel turns any 16 GB+ USB flash drive into a **Ventoy-free, dual-mode AI troubleshooting stick**:

1. **Run Directly Off USB Without Booting (Portable Host Mode):** Plug into any already-running **Windows 10/11 (x64 & ARM64)**, **Linux (x64 & ARM64)**, or **macOS (Apple Silicon)** computer and double-click the launcher. Zero installation, zero host AppData/keychain footprint, and pre-staged Device Bridge tools (`PortableGit`, `cua-driver`, `ripgrep`, `angel-diag`) so your remote Hermes Agent can diagnose and repair the computer immediately.
2. **Direct-Boot Live Rescue OS (Unbootable / Broken PCs):** Boot any x86_64 PC straight from the USB stick (including **UEFI Secure Boot**, no Ventoy required) into a custom 4-layer Ubuntu 24.04.5 Rescue Desktop that auto-launches Nous Hermes Light, includes 47+ hardware/disk/network recovery tools, persists settings on a native `writable` ext4 partition, and shares `HERMES_HOME` credentials & diagnostic reports with Portable Host Mode.

> **Status:** Active field-testing release. Portable Host Mode (including passphrase-locked Credential Vault & cross-PC Device Bridge) is verified on physical Windows hardware, and Direct-Boot Rescue OS is verified under QEMU + OVMF Microsoft Secure Boot emulation.

---

## Dual-Mode USB Layout (Zero Ventoy)

```text
USB Flash Drive (GPT, 16 GB+ recommended, 32 GB ideal)
├── Partition 1: HERMESANGEL (exFAT, visible in Windows/macOS/Linux)
│   ├── Hermes-Angel-Windows.bat          # Windows x64/ARM64 — 1-click launcher
│   ├── Hermes-Angel-macOS.command        # macOS Apple Silicon — 1-click launcher
│   ├── Hermes-Angel-Linux.sh             # Linux x64/ARM64 — 1-click launcher
│   └── HermesAngel/
│       ├── Advanced/                     # Launch-Admin, Launch-SafeGPU, Launch-Ephemeral, Manage-Vault, Run-Quick-Triage
│       ├── vault/                        # Cross-platform AES-256 Credential Vault (vault.ps1, vault.sh)
│       ├── README.md                     # On-USB quick-start guide
│       ├── bin/                          # Official Nous Hermes Light binaries (5 platforms)
│       ├── data/hermes-home/             # Shared portable gateway connections & auth
│       ├── data/user-data/<platform>/    # Isolated Electron state + pre-staged Git/CUA/rg
│       ├── diagnostics/                  # angel-diag.ps1, angel-diag.sh, angel-rescue.sh
│       ├── reports/                      # Timestamped Markdown + JSON triage reports
│       └── skills/hermes-angel-troubleshooter/SKILL.md
├── Partition 2: ANGEL_EFI   (128 MB FAT32 ESP, hidden)  — Microsoft-signed Ubuntu Secure Boot
├── Partition 3: ANGEL_LIVE  (4.25 GB ext4, hidden)      — 4-layer Hermes Angel Rescue OS
└── Partition 4: writable    (~6 GB ext4, hidden)        — Native Ubuntu casper persistence
```

---

## Key Features

- **Zero Host Footprint:** Launchers pass both `--user-data-dir` and `HERMES_HOME` pointing to the USB drive so nothing is written to `%APPDATA%`, `%LOCALAPPDATA%`, or `~/.hermes` on the target computer.
- **One Login, Every Machine — With Optional Passphrase Vault:** Uses Hermes Light's portable token policy (`secure-token-storage.json`) in shared `HERMES_HOME` so signing in once carries across Windows, Linux, macOS, and the Live Rescue OS. Run `HermesAngel\Advanced\Manage-Vault.bat` on Windows, `bash HermesAngel/vault/vault.sh lock` on Portable Linux/macOS, or `angel-vault lock` in Live Rescue OS to lock your saved token at rest with cross-platform **AES-256 + HMAC-SHA256 + PBKDF2 (600k iterations)**, or launch `HermesAngel\Advanced\Launch-Ephemeral.bat` (`--ephemeral`) for a disposable zero-login session (see [SECURITY.md](SECURITY.md)).
- **Instant Device Bridge (Zero Downloads):** Tracks Nous Hermes Light via a single [versions.json](versions.json) manifest (auto-declares the host computer to your remote agent and prompts with a one-click **Allow** card in chat on first use). Pre-stages the exact `pm/lock.json`-pinned **PortableGit**, **cua-driver**, and SHA-256-verified **ripgrep** for each platform.
- **Built-In Triage & Rescue CLIs:**
  - `angel-diag` (Windows PowerShell + Linux/macOS Bash): Zero-dependency read-only collector for hardware, SMART/NVMe health, BSOD minidumps, Event Logs/journalctl, Device Manager errors, network/DNS, processes, and startup items -> saves Markdown reports on all OSes (plus structured JSON on Windows).
  - `angel-rescue` (Live Rescue OS): `scan`, `health`, `mount-ro` (true zero-write read-only mount), `inspect-win` (offline Windows dumps & BitLocker detection), `efi` (`efibootmgr -v`).
  - Remote Agent Skill: Load [src/skills/hermes-angel-troubleshooter/SKILL.md](src/skills/hermes-angel-troubleshooter/SKILL.md) onto your remote Hermes Agent for read-first safety rules and structured triage workflows.
- **4-Layer Secure Boot Rescue OS:** Preserves official Ubuntu 24.04.5 `minimal` -> `minimal.standard` -> `minimal.standard.live` layers (kernel, Secure Boot shim, Wi-Fi/GPU/NVMe firmware) untouched, and stacks a compact `minimal.standard.live.angel.squashfs` overlay (with usr-merge relocation, suppressed Ubuntu installer nag, custom dark theme/wallpaper, pre-extracted Hermes Light, and 47 rescue packages).

---

## Building & Flashing From Source

### Prerequisites
- **Python 3.10+**
- **Docker** (Docker Desktop on Windows/macOS, or native Docker on Linux)
- **16 GB+ USB flash drive** (32 GB recommended)

### Quick Start (One-Command Build)
- **Windows:** Double-click `Build-Hermes-Angel.bat` (or run `.\scripts\Build-Hermes-Angel.ps1 -Latest -RunQemuTest`).
- **Linux / macOS:**
  ```bash
  bash scripts/build-all.sh           # Reproducible build from pinned versions.json
  bash scripts/build-all.sh --latest  # Or resolve newest verified Hermes Light release live
  ```

### Flash Your USB Drive
- **Windows:** Double-click `Flash-Hermes-Angel-USB.bat` (triggers UAC and opens a safe interactive USB disk selector with explicit `YES` confirmation), or run elevated PowerShell:
  ```powershell
  .\scripts\Flash-Hermes-Angel-Native-USB.ps1 -DiskNumber <N> -DriveLetter D
  ```
  The Windows flasher automatically runs `scripts/verify-usb-native.ps1` at the end to verify the 4-partition layout, live exFAT boot, zero host footprint, and tool execution.
- **Linux / macOS:**
  ```bash
  sudo bash scripts/flash-hermes-angel-usb.sh
  ```
  *(Supports `--update-rescue-only /dev/sdX` or `/dev/diskN` to refresh hidden Partition 3 without touching `HERMESANGEL` or saved logins.)*

<details>
<summary>Manual step-by-step build commands</summary>

```bash
# 1. Download official upstream assets & Ubuntu 24.04.5 Desktop ISO into cache/
python scripts/download-assets.py --with-ubuntu-iso

# 2. Build Docker packaging & QEMU Secure Boot verification image (always linux/amd64)
docker build --platform linux/amd64 -t hermes-angel-builder -f Dockerfile.iso-builder .

# 3. Generate branding & stage 5-platform Portable Host Mode
docker run --rm --platform linux/amd64 -v "${PWD}:/work" hermes-angel-builder python3 /work/scripts/generate-branding.py
python scripts/build-portable.py

# 4. Build Rescue OS & native USB partition images + run QEMU OVMF Secure Boot test
docker run --rm --platform linux/amd64 -v "${PWD}:/work" hermes-angel-builder bash /work/scripts/build-native-usb-images.sh
docker run --rm --platform linux/amd64 -v "${PWD}:/work" hermes-angel-builder bash /work/scripts/test-qemu-uefi-boot.sh
```

</details>

---

## First-Time Setup & Credential Vault UX

1. **Zero-friction first launch:** Plug in your USB and double-click `Hermes-Angel-Windows.bat` (or `.command` / `.sh`). Sign into Nous Portal or your self-hosted Hermes gateway once.
2. **One-time login protection prompt:** On the next launch after signing in, Hermes Angel offers a clean native dialog to **Lock with Passphrase** (or **Keep Instant Launch** and never ask again).
3. **Zero lingering terminal windows:** When locked, double-clicking `Hermes-Angel-Windows.bat` opens a sleek native unlock box (with a **Continue Without Login (Guest)** button right on it) and hands off to a silent background auto-relocker that saves refreshed OAuth tokens back to `.vault` and wipes plaintext the instant Hermes Light closes.
4. **Manage anytime:** Open `HermesAngel\Advanced\Manage-Vault.bat` (GUI on Windows), run `bash HermesAngel/vault/vault.sh` (Portable Linux / macOS), or run `angel-vault` (Live Rescue OS) to lock, change passphrase, remove encryption, or wipe saved tokens.

---

## Keeping Hermes Light Up to Date

No upstream binaries are ever stored in this repository. All version pins live in one file: [versions.json](versions.json).

- **Automated Weekly Repo Updates:** [.github/workflows/check-upstream.yml](.github/workflows/check-upstream.yml) checks Nous's official release channel manifest (`releases/channels/canary.json` or `stable.json`) and matching `pm/lock.json` weekly (or on manual workflow trigger), verifies all 5 platform artifacts exist, and opens a PR bumping `versions.json`.
- **One-Command USB Refresh (Preserves Logins & Reports):** Plug in your existing Hermes Angel USB and double-click `Update-Hermes-Angel-USB.bat` (or run PowerShell below). It refreshes `HermesAngel\bin\`, launchers, diagnostics, and pre-staged tools **without touching** `data\hermes-home\` (saved logins/tokens), `user-device-light.json`, or `reports\`:

```powershell
# Refresh Portable Mode with the newest verified Hermes Light release:
.\scripts\Update-Hermes-Angel-USB.ps1 -Latest

# Also rebuild & UAC-update hidden Rescue OS Partition 3 (ANGEL_LIVE) in place:
.\scripts\Update-Hermes-Angel-USB.ps1 -Latest -IncludeRescueOS
```

- **Refresh Rescue OS Partition Only:** If you've already built an updated `build\native-usb\angel-live.ext4.img`, double-click `Update-RescueOS-Only.bat` to flash only hidden Partition 3 without touching `D:\` or your saved logins.

---

## Repository Structure

- `versions.json` — Single source of truth for Hermes Light tag/URLs, pinned `pm/lock.json` tool hashes (`git`, `cua-driver`, `ripgrep`), and SHA-256-verified base Ubuntu ISO.
- `Dockerfile.iso-builder` — `linux/amd64` Ubuntu 24.04 container with `xorriso`, `squashfs-tools`, `e2fsprogs`, `exfatprogs`, `mtools`, `parted`, `ovmf`, and `qemu-system-x86`.
- `Build-Hermes-Angel.bat`, `Flash-Hermes-Angel-USB.bat`, `Update-Hermes-Angel-USB.bat`, `Update-RescueOS-Only.bat` — One-click Windows wrappers for building, flashing, and updating a USB drive.
- `scripts/` — Upstream version resolver, downloader, portable staging, artwork generation, Live ISO/partition builders, QEMU OVMF Secure Boot test harness, interactive USB flashers (Windows/Linux/macOS), non-destructive USB updaters, and verification suites.
- `src/launchers/` — Cross-platform USB root launchers (Windows `.bat`/`.ps1`, Linux `.sh`, macOS `.command`) and `Advanced/` shortcuts.
- `src/vault/` — Cross-platform AES-256 + HMAC-SHA256 Credential Vault (`vault.ps1`, `vault.sh`), silent Windows auto-relocker (`relock-watcher.ps1`), native WinForms GUI (`vault-ui.ps1`), and app icon.
- `src/diagnostics/` — Zero-dependency Windows/Linux/macOS triage (`angel-diag`) and Live Rescue (`angel-rescue`) CLIs.
- `src/live-overlay/` — Custom Live Rescue OS systemd services, desktop entries, GNOME dark-theme schema overrides, and shell banner.
- `src/skills/hermes-angel-troubleshooter/` — Playbook skill for your remote Hermes Agent.
- `docs/assets/` — Official Hermes Angel cover artwork and GitHub social preview banner.

---

## Upstream Attribution & License

Released under the [MIT License](LICENSE). Built on top of [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) (Hermes Light), Ubuntu 24.04 LTS, Git for Windows, `cua-driver`, and `ripgrep`. All upstream binaries are fetched directly from their official release channels during build and are never committed to this repository.
