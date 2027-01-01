# Security & Operational Custody Model

## Credential Vault (Recommended for All USB Sticks)
By default, Hermes Angel sets `secure-token-storage.json` to `{"on":false,"migrated":true}` so your saved Nous Portal or self-hosted Hermes gateway token in `HermesAngel/data/hermes-home/` carries across Windows, Linux, macOS, and the Live Rescue OS without locking to a single computer's OS keychain (DPAPI / macOS Keychain / GNOME Keyring).

To protect your saved login if the USB stick is ever lost or stolen, **lock it with the built-in Passphrase Credential Vault**:
- **Windows:** Double-click `HermesAngel\Advanced\Manage-Vault.bat` → `[1] Lock / Encrypt saved login`.
- **Linux / macOS / Rescue OS:** Run `angel-vault lock` (or `./HermesAngel/vault/vault.sh lock`).

### Vault Cryptography & Runtime Behavior (`HAVAULT1`)
- **Encryption:** AES-256-CBC (PKCS#7, random 128-bit IV) + HMAC-SHA256 (**Encrypt-then-MAC**, constant-time verification).
- **Key Derivation:** PBKDF2-HMAC-SHA256 (`600,000` iterations, random 256-bit salt, independent 256-bit encryption + 256-bit MAC keys).
- **Zero Dependencies:** Uses native Windows .NET (`System.Security.Cryptography`) and native macOS/Linux `python3`/`perl` + `openssl`. Vault files are bit-for-bit interoperable across every OS.
- **Session Hygiene:**
  - On **Linux, macOS, and Live Rescue OS**, the decrypted token lives exclusively in RAM (`/dev/shm` or private `0700` temp dir) — plaintext **never** touches the USB drive — and is securely zeroed and deleted on exit (re-encrypting any refreshed OAuth tokens atomically back to `.vault`).
  - On **Windows**, double-clicking `Hermes-Angel-Windows.bat` opens a clean native Windows unlock dialog (with a built-in **Continue Without Login (Guest)** button and zero lingering console window). A silent background watcher (receiving the passphrase strictly over an anonymous in-memory stdin pipe — never CLI args or disk) waits for Hermes Light to close, re-encrypts any refreshed OAuth tokens back to `.vault`, and securely zero-overwrites and deletes the plaintext file (writing zero token bytes to host `C:\`).
  - After your first sign-in on any OS, Hermes Angel shows a single friendly one-time prompt offering to lock your saved login with a passphrase (or remember "Keep Instant Launch" without asking again).

## Operational Best Practices
- **Use a Dedicated Field-Tech Agent:** Keep a separate Hermes Cloud agent for your troubleshooting USB (without personal email/calendar/private API integrations) to minimize blast radius.
- **Suspected Malware → Boot Direct-Boot Rescue OS:** No software vault can protect an unlocked session against active malware running inside the *same* OS. For suspected-malware PCs, skip Portable Mode and boot **Hermes Angel Rescue OS** from UEFI (or choose **Copy to RAM** so you can unplug the USB after booting).
- **Ephemeral / No-Login Mode:** Use `HermesAngel\Advanced\Launch-Ephemeral.bat` (or pass `--ephemeral` on Linux/macOS/Rescue OS) whenever you want a disposable zero-credential session that never unlocks or touches your saved login.
- **Lost USB:** Immediately revoke the session in Nous Portal or rotate your self-hosted Hermes gateway token.
- **Never Commit Personal Data:** Never commit `HermesAngel/data/` or `HermesAngel/reports/` to Git (`.gitignore` already blocks `build/`, `cache/`, `reports/`, and `*.log`).

## Target Machine Isolation
- Portable launchers pass `--user-data-dir` and `HERMES_HOME` pointing strictly to the USB drive, leaving zero AppData/LocalAppData files on the target computer.
- Hermes Light's Device Bridge strips `HERMES_*`, `*TOKEN*`, `*SECRET*`, and `*PASSWORD*` environment variables before spawning commands on the target machine, and prompts for explicit approval before allowing an agent to execute commands on a new computer.
- In Live Rescue OS mode, `angel-rescue mount-ro` mounts customer partitions **read-only** by default to prevent accidental data loss on failing drives.

## Reporting Issues
Please open a GitHub issue (or private security advisory once public) with reproduction steps and never include real gateway tokens, personal logs, or customer telemetry in reports.
