# Security & Operational Custody Model

## Credential Vault (Recommended for All USB Sticks)
By default, Hermes Angel sets `secure-token-storage.json` to `{"on":false,"migrated":true}` so your saved Nous Portal or self-hosted Hermes gateway token in `HermesAngel/data/hermes-home/` carries across Windows, Linux, macOS, and the Live Rescue OS without locking to a single computer's OS keychain (DPAPI / macOS Keychain / GNOME Keyring).

To protect your saved login if the USB stick is ever lost or stolen, **lock it with the built-in Passphrase Credential Vault**:
- **Windows:** Double-click `HermesAngel\Advanced\Manage-Vault.bat` → click **Lock / Encrypt Saved Login**.
- **Portable Linux / macOS:** Run `bash HermesAngel/vault/vault.sh lock` from the USB root.
- **Live Rescue OS:** Run `angel-vault lock`.

### Vault Cryptography & Runtime Behavior (`HAVAULT1`)
- **Encryption:** AES-256-CBC (PKCS#7, random 128-bit IV) + HMAC-SHA256 (**Encrypt-then-MAC**, constant-time verification with strict `salt`/`iv`/`mac`/block-length validation).
- **Key Derivation:** PBKDF2-HMAC-SHA256 (`600,000` iterations, random 256-bit salt, independent 256-bit encryption + 256-bit MAC keys).
- **Zero Dependencies:** Uses native Windows .NET (`System.Security.Cryptography`) and native Linux/macOS `python3` (in-process `libcrypto` EVP via `ctypes` — zero raw keys in process argv) with a `perl` + `openssl` fallback. Vault files are bit-for-bit interoperable across every OS.
- **Session Hygiene:**
  - On **Linux and Live Rescue OS**, the decrypted token lives in RAM (`/dev/shm` tmpfs when available, falling back to a private `0700` per-user host temp directory) — plaintext **never** touches the USB drive — and is securely zeroed and deleted on exit (atomically re-encrypting any refreshed OAuth tokens back to `.vault`).
  - On **macOS**, the decrypted token lives off the USB drive in a private `0700` per-user host temp directory (`$TMPDIR`; macOS does not mount `/dev/shm` by default) and is securely zeroed and deleted on exit (atomically re-encrypting refreshed OAuth tokens back to `.vault`).
  - On **Windows**, double-clicking `Hermes-Angel-Windows.bat` opens a clean native Windows unlock dialog (with a built-in **Continue Without Login (Guest)** button and zero lingering console window). During the active session, the decrypted token is staged temporarily on the USB stick inside `HermesAngel\data\hermes-home\` so zero token bytes are written to host `C:\`. A silent background watcher (receiving the passphrase strictly as UTF-8 Base64 over an anonymous in-memory stdin pipe — never CLI args or disk) waits for all Hermes Light processes to exit, atomically re-encrypts any refreshed OAuth tokens back to `.vault`, and securely zero-overwrites and deletes the plaintext file.
  - After your first sign-in on Windows, Linux, macOS, or Rescue OS, Hermes Angel shows a single friendly one-time prompt offering to lock your saved login with a passphrase (or remember "Keep Instant Launch" without asking again).

## Operational Best Practices
- **Use a Dedicated Field-Tech Agent:** Keep a separate Hermes Cloud agent for your troubleshooting USB (without personal email/calendar/private API integrations) to minimize blast radius.
- **Suspected Malware → Boot Direct-Boot Rescue OS:** No software vault can protect an unlocked session against active malware running inside the *same* OS. For suspected-malware PCs, skip Portable Mode and boot **Hermes Angel Rescue OS** from UEFI (or choose **Copy to RAM** so you can unplug the USB after booting).
- **Ephemeral / No-Login Mode:** Use `HermesAngel\Advanced\Launch-Ephemeral.bat` (or pass `--ephemeral` on Linux/macOS/Rescue OS) whenever you want a disposable zero-credential session that never unlocks or touches your saved login.
- **Lost USB:** Immediately revoke the session in Nous Portal or rotate your self-hosted Hermes gateway token.
- **Never Commit Personal Data:** Never commit `HermesAngel/data/` or `HermesAngel/reports/` to Git (`.gitignore` already blocks `build/`, `cache/`, `reports/`, `*.log`, `*.vault`, `gateway-connection-tokens.json`, and `.vault-prompt-dismissed`).

## Target Machine Isolation
- Portable launchers pass `--user-data-dir` and `HERMES_HOME` pointing strictly to the USB drive, leaving zero AppData/LocalAppData files on the target computer.
- Hermes Light's Device Bridge strips `HERMES_*`, `*TOKEN*`, `*SECRET*`, and `*PASSWORD*` environment variables before spawning commands on the target machine, and prompts for explicit approval before allowing an agent to execute commands on a new computer.
- In Live Rescue OS mode, `angel-rescue mount-ro` mounts customer partitions **read-only** by default to prevent accidental data loss on failing drives.

## Reporting Issues
Please open a GitHub Security Advisory or GitHub issue with reproduction steps and never include real gateway tokens, personal logs, or customer telemetry in reports.
