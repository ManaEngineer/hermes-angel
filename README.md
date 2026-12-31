# Hermes Angel

**A standalone, plug-and-play USB computer troubleshooting & rescue toolkit built on [Nous Hermes Light](https://github.com/NousResearch/hermes-agent).**

Hermes Angel turns any 16 GB+ USB flash drive into a **Ventoy-free, dual-mode AI troubleshooting stick**:

1. **Run Directly Off USB Without Booting (Portable Host Mode):** Plug into any already-running **Windows 10/11 (x64 & ARM64)**, **Linux (x64 & ARM64)**, or **macOS (Apple Silicon)** computer and double-click the launcher. Zero installation, zero host AppData/keychain footprint, and pre-staged Device Bridge tools (`PortableGit`, `cua-driver`, `ripgrep`, `angel-diag`) so your remote Hermes Agent can diagnose and repair the computer immediately.
2. **Direct-Boot Live Rescue OS (Unbootable / Broken PCs):** Boot any x86_64 PC straight from the USB stick (including **UEFI Secure Boot**, no Ventoy required) into a custom 4-layer Ubuntu 24.04.5 Rescue Desktop that auto-launches Nous Hermes Light, includes 47+ hardware/disk/network recovery tools, persists settings on a native `writable` ext4 partition, and shares `HERMES_HOME` credentials & diagnostic reports with Portable Host Mode.

> **Status:** Early field-testing release (starting private prior to public launch). Hardware boot verification has passed under real QEMU + OVMF Microsoft Secure Boot emulation and Windows exFAT USB smoke testing; additional real-world hardware testing is underway.

---

## Dual-Mode USB Layout (Zero Ventoy)

```text
USB Flash Drive (GPT, 16 GB+ recommended, 32 GB ideal)
├── Partition 1: HERMESANGEL (exFAT, visible in Windows/macOS/Linux)
│   ├── Hermes-Angel-Windows.bat          # Windows x64/ARM64 — 1-click launcher
│   ├── Hermes-Angel-macOS.command        # macOS Apple Silicon — 1-click launcher
│   ├── Hermes-Angel-Linux.sh             # Linux x64/ARM64 — 1-click launcher
│   └── HermesAngel/
│       ├── Advanced/                     # Launch-Admin.bat, Launch-SafeGPU.bat, Run-Quick-Triage.bat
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
- **One Login, Every Machine:** Uses Hermes Light's portable plain-text token policy (`secure-token-storage.json`) in shared `HERMES_HOME` so signing into Nous Portal or a self-hosted Hermes gateway once carries across Windows, Linux, macOS, and the Live Rescue OS (see [SECURITY.md](SECURITY.md) for physical custody best practices).
- **Instant Device Bridge (Zero Downloads):** Powered by Hermes Light `canary.20261231T064742Z-v1.1.2` (which automatically declares the host computer to your remote agent and prompts with a one-click **Allow** card in chat on first use). Pre-stages the exact `pm/lock.json`-pinned **PortableGit 2.56.1+1**, **cua-driver 0.82.1**, and SHA-256-verified **ripgrep 15.2.0** for each platform.
- **Built-In Triage & Rescue CLIs:**
  - `angel-diag` (Windows PowerShell + Linux/macOS Bash): Zero-dependency read-only collector for hardware, SMART/NVMe health, BSOD minidumps, Event Logs/journalctl, Device Manager errors, network/DNS, processes, and startup items -> saves Markdown + JSON reports.
  - `angel-rescue` (Live Rescue OS): `scan`, `health`, `mount-ro` (read-only by default), `inspect-win` (offline Windows dumps & BitLocker detection), `efi` (`efibootmgr -v`).
  - Remote Agent Skill: Load [src/skills/hermes-angel-troubleshooter/SKILL.md](src/skills/hermes-angel-troubleshooter/SKILL.md) onto your remote Hermes Agent for read-first safety rules and structured triage workflows.
- **4-Layer Secure Boot Rescue OS:** Preserves official Ubuntu 24.04.5 `minimal` -> `minimal.standard` -> `minimal.standard.live` layers (kernel, Secure Boot shim, Wi-Fi/GPU/NVMe firmware) untouched, and stacks a clean 176 MB `minimal.standard.live.angel.squashfs` overlay (with usr-merge relocation, suppressed Ubuntu installer nag, custom dark theme/wallpaper, pre-extracted Hermes Light, and 47 rescue packages).

---

## Building From Source

### Prerequisites
- **Python 3.10+**
- **Docker** (Docker Desktop on Windows/macOS, or native Docker on Linux)
- **16 GB+ USB flash drive** (32 GB recommended)

### 1. Download Official Upstream Assets
Fetches and cryptographically verifies official Nous Hermes Light builds, pinned `cua-driver`, `ripgrep`, and the base Ubuntu 24.04.5 Desktop ISO into `cache/` (gitignored):

```bash
python scripts/download-assets.py --with-ubuntu-iso
```

### 2. Build the Docker Packaging & QEMU Verification Image

```bash
docker build -t hermes-angel-builder -f Dockerfile.iso-builder .
```

### 3. Generate Branding & Stage the Cross-Platform Portable Suite

```bash
docker run --rm -v "${PWD}:/work" hermes-angel-builder python3 /work/scripts/generate-branding.py
python scripts/build-portable.py
```

### 4. Build Native Ventoy-Free Partition Images & Run QEMU UEFI Secure Boot Test

```bash
docker run --rm -v "${PWD}:/work" hermes-angel-builder bash /work/scripts/build-native-usb-images.sh
docker run --rm -v "${PWD}:/work" hermes-angel-builder bash /work/scripts/test-qemu-uefi-boot.sh
```

### 5. Flash Your USB Drive (Windows)
Double-click `Flash-Hermes-Angel-USB.bat` (triggers UAC and opens a safe interactive USB disk selector with explicit `YES` confirmation), or run elevated PowerShell:

```powershell
.\scripts\Flash-Hermes-Angel-Native-USB.ps1 -DiskNumber <N> -DriveLetter D
```

The flasher automatically runs `scripts/verify-usb-native.ps1` at the end to confirm partition layout, live exFAT launch, zero host footprint, and tool execution.

---

## Repository Structure

- `Dockerfile.iso-builder` — Ubuntu 24.04 container with `xorriso`, `squashfs-tools`, `e2fsprogs`, `exfatprogs`, `mtools`, `parted`, `ovmf`, and `qemu-system-x86`.
- `scripts/` — Download, portable staging, artwork generation, Live ISO/partition builders, QEMU OVMF Secure Boot test harness, interactive USB flasher, and verification suites.
- `src/launchers/` — Cross-platform USB root launchers (Windows `.bat`/`.ps1`, Linux `.sh`, macOS `.command`).
- `src/diagnostics/` — Zero-dependency Windows/Linux/macOS triage (`angel-diag`) and Live Rescue (`angel-rescue`) CLIs.
- `src/live-overlay/` — Custom Live Rescue OS systemd services, desktop entries, GNOME dark-theme schema overrides, and shell banner.
- `src/skills/hermes-angel-troubleshooter/` — Playbook skill for your remote Hermes Agent.

---

## Upstream Attribution & License

Released under the [MIT License](LICENSE). Built on top of [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent) (Hermes Light), Ubuntu 24.04 LTS, Git for Windows, `cua-driver`, and `ripgrep`. All upstream binaries are fetched directly from their official release channels during build and are never committed to this repository.
