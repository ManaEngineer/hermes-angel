# Security & Operational Custody Model

## Physical USB Custody & Portable Credentials
Hermes Angel configures Nous Hermes Light with `secure-token-storage.json` set to `{"on":false,"migrated":true}` so your saved Nous Portal sign-in or self-hosted Hermes gateway token in `HermesAngel/data/hermes-home/` works across Windows, Linux, macOS, and the Live Rescue OS without locking tokens to a single host's OS keychain (DPAPI / macOS Keychain / GNOME Keyring).

**Treat your flashed Hermes Angel USB like a hardware security key:**
- Anyone with physical access to the USB drive can read `HermesAngel/data/hermes-home/gateway-connection-tokens.json`.
- If you lose the USB drive, immediately revoke its session in Nous Portal or rotate your self-hosted Hermes gateway token.
- Never commit `HermesAngel/data/` or `HermesAngel/reports/` to Git.

## Target Machine Isolation
- Portable launchers pass `--user-data-dir` and `HERMES_HOME` pointing strictly to the USB drive, leaving zero AppData/LocalAppData files on the target computer.
- Hermes Light's Device Bridge strips `HERMES_*`, `*TOKEN*`, `*SECRET*`, and `*PASSWORD*` environment variables before spawning commands on the target machine, and prompts for explicit approval before allowing an agent to execute commands on a new computer.
- In Live Rescue OS mode, `angel-rescue mount-ro` mounts customer partitions **read-only** by default to prevent accidental data loss on failing drives.

## Reporting Issues
Please open a GitHub issue (or private security advisory once public) with reproduction steps and never include real gateway tokens, personal logs, or customer telemetry in reports.
