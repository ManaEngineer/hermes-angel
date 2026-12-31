# HERMES ANGEL — Plug-and-Play Computer Troubleshooting USB
Powered by **Nous Hermes Light** (`canary.20261230T064714Z-v1.1.2`) + **Ubuntu 24.04.5 LTS Live Rescue OS**

Hermes Angel is a **standalone, direct-booting, Ventoy-free** plug-and-play USB toolkit with **two seamless modes**, **zero installation** on target PCs, and **shared saved gateway connections** across every platform.

---

## Mode 1: Troubleshoot an Already-Running Computer (Windows / Linux / macOS)

Plug this USB stick into any running computer and launch:

| OS | What to Run | Notes |
|---|---|---|
| **Windows 10/11 (x64 & ARM64)** | Double-click `Launch-Hermes-Angel.bat` | Auto-detects x64/ARM64. Zero host footprint (`--user-data-dir`). Pre-staged Git Bash, `cua-driver`, `ripgrep`, and `angel-diag`. |
| **Windows (Admin Repair Mode)** | Double-click `Launch-Hermes-Angel-Admin.bat` | Elevated mode for `sfc`, `dism`, `chkdsk`, Event Log/Driver repair. |
| **Windows (Broken GPU Driver)** | Double-click `Launch-Hermes-Angel-SafeGPU.bat` | Disables GPU acceleration (`--disable-gpu`) for crash-prone display drivers. |
| **Windows (Offline Quick Triage)** | Double-click `Run-Quick-Triage.bat` | Instant hardware/SMART/BSOD/EventLog/Network report saved to `HermesAngel\reports\`. |
| **Linux (x64 & ARM64)** | Run `./Launch-Hermes-Angel.sh` | Handles `noexec` USB mounts, missing `libfuse2`, and AppArmor sandbox automatically. |
| **macOS (Apple Silicon)** | Double-click `Launch-Hermes-Angel.command` | Extracts signed `.app` cleanly to `/tmp` while keeping all config/state on USB. |

### First-Time Setup (Done Once, Works Everywhere!)
1. Launch Hermes Angel on any computer (or in Live Rescue OS).
2. Click **Sign in with Nous Portal** OR **Connect to a self-hosted agent** (your VPS / home lab Hermes gateway).
3. Connections and tokens save to `HermesAngel/data/hermes-home/` (portable plain-text policy; no host keychain lock-in!).
4. When your remote Hermes Agent requests **Execution on this computer**, click **Allow** to give it live shell + computer-use access.
5. Tell your agent: *"Run `angel-diag` and diagnose this computer"* (or load `HermesAngel/skills/hermes-angel-troubleshooter/SKILL.md` onto your remote Hermes Agent).

---

## Mode 2: Direct-Boot Live Rescue OS (Dead / Unbootable / Locked / Broken PC)

No Ventoy needed — this USB boots **directly** (including **UEFI Secure Boot**):
1. Plug the USB into the broken PC and open the Boot Menu (`F12`, `F11`, `F8`, `Esc`, or `Del` at power-on).
2. Select the USB drive — **Hermes Angel Rescue OS** boots straight up (5-second boot menu with **Persistent** selected by default):
   - **Hermes Angel Rescue OS (Persistent)** — default, saves Wi-Fi, logins, tools & settings on the dedicated hidden `writable` ext4 partition.
   - **Safe Graphics (`nomodeset`)** — for black screens or broken NVIDIA/AMD display drivers.
   - **Copy to RAM (`toram`)** — loads OS into RAM so you can unplug the USB after boot.
   - **Ephemeral (`nopersistent`)** — clean stateless boot.
3. The desktop opens directly into **Hermes Angel** with **Nous Hermes Light** launching automatically, and mounts this `HERMES_ANGEL` drive at `/mnt/hermes-usb` so your saved gateway credentials and `reports/` sync seamlessly with Windows/Linux/macOS Mode 1!
4. Built-in rescue tools ready immediately: `angel-diag`, `angel-rescue` (`scan`, `health`, `mount-ro`, `inspect-win`, `efi`), `smartctl`, `nvme`, `gparted`, `testdisk`, `ddrescue`, `chntpw`, `efibootmgr`, `gdisk`, `hdparm`, `sensors`, `memtester`, `stress-ng`, `nmap`, `mtr`, `iperf3`, `tcpdump`, `rg`, `cua-driver`.

---

## Native Partition Layout (Zero Ventoy)
- **Partition 1 (`HERMESANGEL`, exFAT, visible):** Portable Host Mode (`Launch-Hermes-Angel.*`, `HermesAngel/`), shared `hermes-home/`, `reports/`, and ~15+ GB free space for backups.
- **Partition 2 (`ANGEL_EFI`, FAT32 ESP, hidden):** Microsoft-signed Ubuntu 24.04.5 Secure Boot UEFI loader (`shimx64` + `grubx64`).
- **Partition 3 (`ANGEL_LIVE`, ext4, hidden):** 4-layer Hermes Angel Rescue OS (`/casper/` + `/.disk/` + `/boot/grub/`).
- **Partition 4 (`writable`, ext4, hidden):** Dedicated native Ubuntu `casper` persistence partition (~6 GB).
