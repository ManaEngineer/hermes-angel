<#
.SYNOPSIS
  Hermes Angel — Silent Background Auto-Relocker & Ephemeral Cleaner (Windows)
.DESCRIPTION
  Runs completely hidden after Hermes Light launches so no black console window lingers
  in the user's taskbar and clicking X cannot accidentally abort vault re-locking.
  - Receives vault passphrase over an anonymous in-memory stdin pipe (NEVER CLI args or disk).
  - Waits for Hermes Light to exit, re-encrypts any refreshed OAuth tokens into .vault,
    and securely zero-overwrites + deletes the plaintext token file.
  - Also cleans up temporary Ephemeral session directories on exit.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][int]$TargetPid,
    [string]$HermesHome = "",
    [string]$VaultScript = "",
    [string]$InitialHash = "",
    [string]$EphemeralRoot = "",
    [switch]$RelockVault
)

$ErrorActionPreference = "SilentlyContinue"

$secPass = $null
if ($RelockVault) {
    $line = [Console]::In.ReadLine()
    if ($null -ne $line -and $line.Length -gt 0) {
        $secPass = ConvertTo-SecureString $line -AsPlainText -Force
        $line = ""
    }
}

# Wait for the main Hermes Light process to exit
try {
    $proc = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
    if ($proc) {
        $proc.WaitForExit()
    }
} catch {}

# Brief grace wait in case Electron child processes are flushing token writes
Start-Sleep -Milliseconds 1200

if ($RelockVault -and $HermesHome) {
    $plainToken = Join-Path $HermesHome "gateway-connection-tokens.json"
    if (Test-Path $plainToken) {
        try {
            $afterHash = (Get-FileHash -Algorithm SHA256 -Path $plainToken).Hash
            if ($secPass -and $VaultScript -and (Test-Path $VaultScript) -and ($afterHash -ne $InitialHash)) {
                & $VaultScript -Action lock -HermesHome $HermesHome -PassphraseSecure $secPass | Out-Null
            } else {
                # Unchanged: zero-overwrite and delete plaintext, preserving original encrypted .vault
                $len = (Get-Item $plainToken).Length
                if ($len -gt 0) {
                    $zeros = New-Object byte[] ([Math]::Min($len, 65536))
                    $fs = [System.IO.File]::Open($plainToken, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write)
                    try {
                        $rem = $len
                        while ($rem -gt 0) {
                            $c = [Math]::Min($rem, $zeros.Length)
                            $fs.Write($zeros, 0, $c)
                            $rem -= $c
                        }
                        $fs.Flush()
                    } finally {
                        $fs.Dispose()
                    }
                }
                Remove-Item -Force -ErrorAction SilentlyContinue $plainToken
            }
        } catch {}
    }
}

if ($EphemeralRoot -and (Test-Path $EphemeralRoot)) {
    for ($i = 0; $i -lt 5; $i++) {
        Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $EphemeralRoot
        if (-not (Test-Path $EphemeralRoot)) { break }
        Start-Sleep -Milliseconds 500
    }
}
